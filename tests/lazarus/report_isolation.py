# SPDX-License-Identifier: GPL-2.0-or-later
"""Validate a complete isolation campaign and judge it by the frozen rules.

Exit code 0: everything passed. 3: the evidence is complete and valid and all shared
parts passed, but at least one graph method is not eligible for at least one server.
4: no row failed, but the operator has to rule on a row: one without enough overlap,
or one that is over a limit and by the contract only shown.
1: anything else. No code opens the gate."""
import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass, field
import hashlib
from itertools import groupby
import json
import math
from pathlib import Path
import random
import re
import statistics

LANES = ("peer", "live-cpp-0", "live-cpp-1", "live-cpp-1-product", "live-c-0", "live-c-1", "live-py-0")
PEER = ("256k", "2m-4k-pieces", "8m", "8m-two-roots", "8m-string",
        "2m-nested-two-roots", "2m-utf8", "2m-delay10", "16m-over-cap",
        "burst-2m", "delay40", "type")
TYPE = ("2m-drip", "8m-two-roots")
EDIT_DELAY = 400  # ms, the timer in LspDocuments.pas
VARIANTS = ("m7", "candidate")
OPS = ("completion", "definition", "rename", "hover")
# The rest of the contract's foreground actions, in one scenario of their own: a
# definition right after a typed character, code actions, the navigation history and
# a definition in a second project while the graph asks in the first.
MORE = ("edit-now", "code-action", "back", "other-root")
LOST = 10000  # ms. A diagnostic that did not appear by then is a failure, not a discard
STREAMS = ("stream", "stream-free")  # short requests all the time, while diagnostics are awaited
DIAGNOSTIC = ("stream-free",)  # shown, not judged
DELAYED, DELAY = "delay40", 40  # ms. How long this peer cannot be interrupted. Only that much is excused
FREE = 5  # attempts of stream-free in each round: it only shows why the pauses are needed
SLICE = r"(\d+) over2=(\d+) over8=(\d+) longest=(\S+)"
SLICES = re.compile(rf"slices (\S+) witness {SLICE} ticks {SLICE}")
SERVERS = re.compile(r"servers starts=(\d+) sessions=(\d+) exe=(.+)")

# The least a campaign must contain, whatever its plan says: rounds and attempts.
ENOUGH = {lane: (3, 40) for lane in LANES}
NEAR = 5  # ms. Closer to a limit than this needs MANY attempts in at least STARTS starts
MANY, STARTS = 400, 8
MANY_TRIES = 16  # tries for one counted attempt
SWAPPED = ("live-cpp-0", "live-c-1", "live-cpp-1-product")  # M7 first in the even rounds
ANSWER = re.compile(r"answer (\S+) ms=(\S+) least=\S+ most=\S+")
PARTS = {"main": "main campaign", "files": "campaign for changed files"}
PLANS = ("plan.json", "plan-first.json", "manifest.json")
CONTROL = "789d3fd42bfc70ac84bda1b60e3cabbe1b90f649"
WAIT = 50  # ms
MEMORY = ("8m-locations", "32m-wide", "most-wide", "32m-locations")  # each also with -graph
MEMORY_ALONE = ("63m-locations", "65m-wide")
DIALOGS = {"dialog-peer": (10, 140), "dialog-live-cpp-0": (10, 140)}
OTHERS = 10  # % of the machine that other work may take on average during a step
SLOW, OVER, OVER_ALL = "slower than M7 without the graph", "over limit", "over limit with all tries"
FILES = ("quiet", "build", "save", "burst", "switch", "steady")
FILE_OPS = ("completion", "hover", "definition", "diagnostics", "typing")
TOLD, CONDITIONS = "m7-told", ("m7", "m7-told", "off", "candidate")
# Four processes of each condition, each condition once at each place of the order.
# The plan of the campaign must say the same before it begins.
FORM, FORM_CONDITIONS, FORM_WARMUPS = ("switch", "steady"), ("m7", "off", "candidate"), 3
FILE_PLAN = dict(rounds=4, attempts=25, order=[[*CONDITIONS[n:], *CONDITIONS[:n]] for n in range(4)],
                 form_rounds=3, form_groups=35, form_order=[[*FORM_CONDITIONS[n:], *FORM_CONDITIONS[:n]] for n in range(3)],
                 rule="all rounds count, a round that differs clearly is flagged")
ERRORS = (OSError, ValueError, TypeError, KeyError, AttributeError)
LATE = re.compile(r"graph late=(\d+) of (\d+) limit_ms=5000")
MESSAGE_LIMIT, GRAPH_BUDGET = 512, 24  # MiB: LspMessageCost, smallest budget in M8_ARCHITECTURE.md

# Printed in every report, so that nothing is left out silently.
NOT_COVERED = (
    "Files changed by other programs: only typing is measured in the real main form. Completion, hover, definition and "
    "diagnostics are measured in the sessions, until the answer is there and not until it is drawn.",
    "Memory while an arriving graph reply is being withdrawn: the memory cases wait until both graph replies are stored.",
    "Graph replies on a busy machine: other work is kept away, so a decoder that gets no processor time is counted here if it "
    "happens, but it is not provoked.",
    "The refusal of a request by a text count and its visible gap: it exists only in the harness, no product code can be tested.",
    "The budgets of 64 and 128 MiB for larger workspaces. Only the smallest one, 24 MiB, is measured.",
    "Hover dismissal by the mouse, and code actions that change something, under graph load.",
    "Unsaved headers and failed snapshot reads with live servers. The isolation tests cover them with the test peer.",
    "The order in a live lane is not fully balanced. Graph off and on share one process and are each first in half of "
    "the pairs, but M7 is another program, and two programs cannot share three rounds equally. M7 comes first in two "
    "rounds of three lanes and in one round of the other three.",
    "Processor time and memory of the language servers themselves.",
)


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


# Scenarios of IsolationShort.pas. The bench runs them only if named, the report
# always requires them. Name to (check, lanes).
CLOSED = ("live-py-0",)
INDEXED = ("live-cpp-1", "live-c-1")
OPEN = ("live-cpp-0", "live-cpp-1", "live-c-0", "live-c-1", "live-py-0")
METHODS = {"definition": (check_one, OPEN), "prepare": (check_one, OPEN), "outgoing": (check_one, OPEN),
           "closed-outline": (check_closed, CLOSED), "sized-incoming": (check_sized, INDEXED),
           "commands": (check_symbols, OPEN)}

# What the graph asked for in each scenario, for the table of eligible methods.
ASKED = {"outline": "textDocument/documentSymbol", "symbols": "workspace/symbol", "commands": "workspace/symbol",
         "references": "textDocument/references", "edit-references": "textDocument/references",
         "incoming": "callHierarchy/incomingCalls", "edit-incoming": "callHierarchy/incomingCalls",
         "sized-incoming": "callHierarchy/incomingCalls, at most 100,000 bytes",
         "definition": "textDocument/definition", "prepare": "textDocument/prepareCallHierarchy",
         "outgoing": "callHierarchy/outgoingCalls", "closed-outline": "textDocument/documentSymbol of closed files",
         "stream": "short requests at the pace of the product"}


def scenarios_of(lane):
    if lane == "peer":
        return PEER
    if lane.endswith("-product"):  # only its reference limit differs
        return ("references", "edit-references")
    return tuple(s for s in LIVE if lane.split("-")[1] in KINDS.get(s, ("cpp", "c", "py"))) + STREAMS + \
        tuple(s for s in METHODS if lane in METHODS[s][1])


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
        elif scenario == "commands":
            for op in MORE:
                yield scenario, op
        else:
            for op in OPS:
                yield scenario, op
            # An edit just before would delay the diagnostics by itself.
            if lane != "peer" and not scenario.startswith("edit-"):
                yield scenario, "diagnostics"


def quota(target, attempts):
    return min(FREE, attempts) if target == "stream-free" else attempts


def most_tries(target):
    """The bench gives up after so many tries for each planned attempt. An attempt with a
    diagnostic takes over 2 s. With Pyright the product sends nothing until the diagnostic
    is there, and with clangd one try in 6 to 30 overlaps. 100 overlaps could not be had
    reliably in 4 hours, see M8_3A_QUALIFICATION.md, so these rows need a ruling."""
    return 3 if target == "stream" else 32


def check_response(lane, target, op, active, fields, foreground, changed=0):
    """Recompute overlap and validate even replies which the broker discarded.
    changed: when the change was sent whose diagnostic is awaited."""
    wire, delivery = fields[:2]
    size, items, files, sent, first, last = map(int, fields[2:])
    keys, loose = op.startswith("type-"), op == "diagnostics"
    if active and target in STREAMS:
        # Requests started between change and diagnostic (size), answered, failed, started in
        # all, then when the first of them was written and when the diagnostic arrived.
        require(wire == delivery == "stream" and sent > 0 and sent >= size >= 0 and files == 0 < foreground
                and 0 <= first and 0 < last <= foreground + 10 and (size > 0 or first == 0), "bad stream")
        return 0 < first < last
    if not active:
        require(fields == ["off", "off"] + ["0"] * 6, "unexpected graph activity")
        return False
    if wire == "unsent":  # the diagnostic was there first
        require(loose and delivery == "unsent" and not any((size, items, files, sent, first, last)), "unsent request")
        return False
    require(0 < sent and 0 < first <= last and size > 0 and foreground > 0, "missing wire data")
    if wire == "cancelled":
        require(lane != "peer" and (delivery == "preempted" or (loose or op == "edit-now") and delivery == "stale")
                and items == files == 0, "unexpected cancellation")
        return False
    require(wire == "ok" and items > 0, f"bad graph response {wire}")
    require(delivery in ("answered", "capped", "preempted")
            or ((keys or loose or op == "edit-now") and delivery == "stale")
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
        # The peer's load is the arrival of the reply itself.
        return sent < foreground < last
    require(32 * items <= size <= 8388608, "live body size")
    check = LIVE.get(target) or METHODS[target][0]
    require(check(lane, size, items, files), f"incomplete answer {items} {files}")
    # A real server is free again when its answer begins to arrive. What the editor
    # asks after that waits for nothing. Its work delays a diagnostic also after the reply,
    # but not if the whole answer was there before the change.
    return sent < foreground and (last > changed if loose else foreground < first)


@dataclass
class Stats:
    latency: list = field(default_factory=list)
    others: list = field(default_factory=list)  # measured, but no answer was under way
    worst: float = 0    # longest wait that graph work can have caused, in all attempts
    longest: float = 0  # the same without that question
    apart: int = 0      # waits over 50 ms that ended before any graph work began
    warmups: int = 0
    warmest: float = 0  # the longest warm-up, and its longest wait
    warmwait: float = 0
    cold: int = 0  # warm-ups with a wait over 50 ms that graph work can have caused
    skipped: int = 0
    cancellations: int = 0
    lost: int = 0
    phases: Counter = field(default_factory=Counter)
    spans: list = field(default_factory=list)  # ms from the graph's request to the first byte
    deliveries: Counter = field(default_factory=Counter)
    turns: list = field(default_factory=list)  # stream: ms from the change to the graph's first answer
    pairs: list = field(default_factory=list)  # a wait over 50 ms: (graph off, graph on)
    halves: bool = False  # decided by the bench's calibration, before the first attempt
    denied: int = 0  # rounds whose measured answers took longer than the calibration said
    during: int = 0  # diagnostics of a method: counted attempts whose request came after the change

    def record(self, row, lane, key, pressure, variant="candidate"):
        """Returns whether a wait over 50 ms counts here. Warm-ups return None."""
        latency, stall, dialog = map(number, (row[10], row[11], row[13]))
        require(latency > 0 and stall > 0 and int(row[12]) > 0, "unmeasured operation")
        require((key[1] in ("rename", "diagnostics")) == (dialog > 0) and dialog <= latency, "rename dialog timing")
        stages = [number(stage, signed=True) if stage else None for stage in row[33:40]]
        since, _ = number(row[40], signed=True), number(row[41])
        waited = number(row[42])
        loose, typing = key[1] == "diagnostics", key[1].startswith("type-")
        require(key[1] in ("rename", "edit-now") or (0 < waited < latency if loose else waited == 0), "waiting time")
        require(not loose or latency <= LOST, "diagnostic timing")
        foreground = int(row[21])
        # In 0.1 us, as the wire times.
        changed = round(foreground - 10000 * (latency - waited)) if loose else 0
        a = check_response(lane, key[0], key[1], pressure, row[15:21] + row[22:24], foreground, changed)
        both = pressure and key[0].endswith("two-roots")
        b = check_response(lane, key[0], key[1], both, row[24:32], foreground)
        overlap = a and (b or not both)
        require(row[32] == "1" and row[14] == str(int(overlap)), "inconsistent pressure")
        if variant == "candidate" and not typing and not loose and key[1] != "back":
            self.check_units(stages, latency + waited, row, lane == "peer" and overlap)
        wait = self.attributable(row, stall, since, pressure)
        if int(row[7]) <= 3:
            self.warmups += 1
            self.warmest, self.warmwait = max(self.warmest, latency), max(self.warmwait, stall)
            self.cold += max(wait, latency if typing else 0) > WAIT
            self.lost += loose and latency >= LOST
            return None
        self.longest = max(self.longest, stall)
        self.apart += stall > WAIT >= wait
        self.worst = max(self.worst, wait, latency if typing else 0)
        if row[47]:
            require(pressure and key[0] in STREAMS, "unexpected turn")
            self.turns.append(number(row[47]))
        if pressure:
            self.deliveries[row[16]] += 1
            if not overlap:
                self.lost += loose and latency >= LOST
                if row[15] == "cancelled":
                    self.cancellations += 1
                else:
                    self.skipped += 1
                self.others.append(latency)
                return wait > WAIT
            sent, first = int(row[20]), int(row[22])
            if loose and key[0] not in STREAMS and latency < LOST:
                # Between the change and the diagnostic, in 0.1 us as the wire times.
                span = 10000 * (latency - waited)
                self.during += foreground - sent <= span + 1000
                self.phases[min(3, max(0, int(4 * (1 - (foreground - sent) / span))))] += 1
            elif not loose and lane != "peer":
                self.phases[4 * (foreground - sent) // (first - sent)] += 1
                self.spans.append((first - sent) / 10000)
        self.lost += loose and latency >= LOST
        self.latency.append(latency)
        return wait > WAIT

    @staticmethod
    def check_units(stages, shown, row, held):
        """Milliseconds of the editor against each other and against the clock of the wire."""
        written, frame = stages[1:3]
        require(written is not None and frame is not None, "no times of the editor's request")
        require(shown + .001 >= frame, "shown before the answer came")
        if held:  # the peer sends the editor's answer behind the whole reply of the graph
            require(frame - written >= (int(row[23]) - int(row[21])) / 10000 - .5, "times of two clocks disagree")

    @staticmethod
    def attributable(row, stall, since, pressure):
        """The longest wait that graph work can have caused. A wait is left out only if
        it ended before the editor gave this attempt's first request to the broker, and
        only if nothing of an earlier attempt was still under way."""
        began, late, ended, clean = row[43], number(row[44]), number(row[45], signed=True), row[46]
        require(clean in ("0", "1") and abs(since + stall - ended) < .002, "the end of the longest wait")
        if not pressure:
            require(began == "" and late == 0 and clean == "1", "graph work without a graph")
            return stall
        if began == "":  # a diagnostic that came before the request
            require(late == 0 and row[15] == "unsent", "no begin of the graph's work")
            return stall
        began = number(began, signed=True)
        require(late <= stall if ended <= began else late == stall, "a wait after the begin of graph work is missing")
        return late if clean == "1" and began > 0 else stall

    def p95(self, others=False):
        return p95(self.latency + (self.others if others else []))

    def tries(self):
        """Attempts with a graph request for each one that counts."""
        return (len(self.latency) + len(self.others)) / max(1, len(self.latency))

    def parts(self):
        """Quarters of the time until the answer began, or halves if the calibration found
        under a millisecond. The bench cannot place a request in a quarter of that."""
        quarters = [self.phases[i] for i in range(4)]
        if self.halves:
            return [quarters[0] + quarters[1], quarters[2] + quarters[3]]
        return quarters


def p95(values):
    values = sorted(values)
    return values[math.ceil(.95 * len(values)) - 1]


def increase_range(m7, off, on, seed):
    """95% range of the increase if attempts were drawn anew from the same ones.
    A drawn p95 is an order statistic, so its rank comes from a beta distribution."""
    source = random.Random(seed)

    def draw(values):
        n = len(values)
        rank = math.ceil(.95 * n)
        return values[min(n - 1, int(n * source.betavariate(rank, n - rank + 1)))]

    arms = [sorted(group.latency) for group in (m7, off, on)]
    drawn = sorted(draw(arms[2]) - min(draw(arms[0]), draw(arms[1])) for _ in range(1000))
    return drawn[24], drawn[974]


def rows(data, meta, digest):
    for i, line in enumerate(data.splitlines(), 1):
        row = line.split(",")
        require(len(row) == 48 and row[:4] == [meta["run"], meta["variant"], str(meta["round"]), str(i)],
                f"bad run, round, sequence or column count at row {i}")
        digest.update((",".join(row[4:]) + "\n").encode())
        yield row


def pair_key(row):
    return row[4], "type" if row[6].startswith("type-") else row[6], int(row[7])


def check_pairs(data, meta, selected, seen, answers):
    lane, variant, planned = meta["set"], meta["variant"], meta["attempts"]
    expected = set(cases(lane, selected))
    stats, counts, orders = defaultdict(Stats), Counter(), defaultdict(dict)
    if lane != "peer" and variant == "candidate":
        for target in selected:
            if target not in STREAMS:
                require(target in answers, f"no calibration of {target}")
                for case in cases(lane, [target]):
                    stats[case, "on"].halves = answers[target] < 1
    latest = Counter()
    digest = hashlib.sha256()

    def satisfied(case):
        """The bench stops here. Commands to a real server need every quarter as well."""
        group = stats[case, "on"]
        if len(group.latency) < quota(case[0], planned):
            return False
        return lane == "peer" or case[1] == "diagnostics" or min(group.parts()) >= planned // 10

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
            require(any(not satisfied((target, c)) for c in commands), f"attempt after qualifying quota {key}")
        counts[key] += 1
        require(n == counts[key] and n <= most_tries(target) * quota(target, planned) + 3, f"duplicate or missing attempt {key} {n}")
        require(len(group) == (1 if variant == "m7" else 2) * width, f"broken pair {key} {n}")
        off = ("edit-off" if target.startswith("edit-") else
               "burst-off" if target == "burst-2m" else "off")
        sides = [r[5] for r in group[::width]]
        require(set(sides) == ({off} if variant == "m7" else {off, target}), f"wrong controls {key}")
        orders[key][n] = sides[0]
        # Drawn for four pairs, then turned round for four.
        require(variant == "m7" or (n - 1) % 8 < 4 or orders[key][n - 4] != sides[0], f"order of the sides {key} {n}")
        waits = {}
        for i, row in enumerate(group):
            k = i % width + 1 if typing else 0
            command = ("type-first" if k == 1 else "type-next") if typing else op
            case = target, command
            require(case in expected and row[6] == command and int(row[8]) == k
                    and row[5] == sides[i // width], f"unexpected case or key {row[3:9]}")
            require(int(row[9]) >= 0, "negative phase")
            pressure = row[5] == target
            arm = "on" if pressure else "off" if variant == "candidate" else "m7"
            waits[k, arm] = stats[case, arm].record(row, lane, case, pressure, variant)
        if variant == "candidate" and n > 3:
            for k in {k for k, _ in waits}:
                command = ("type-first" if k == 1 else "type-next") if typing else op
                stats[(target, command), "on"].pairs.append((waits[k, "off"], waits[k, "on"]))
    # Halves are only for answers that really begin within a millisecond.
    for target in selected:
        groups = [group for (case, _), group in stats.items() if case[0] == target and group.halves]
        spans = [span for group in groups for span in group.spans]
        if spans and statistics.median(spans) >= 1:
            for group in groups:
                group.halves, group.denied = False, 1
    fingerprint = digest.digest()
    require(fingerprint not in seen, "replayed CSV with changed run or round")
    seen.add(fingerprint)
    for case in sorted(expected):
        target, op = case
        key = target, "type" if op.startswith("type-") else op
        attempts = quota(target, planned)
        require(counts[key] >= attempts + 3, f"missing or incomplete {case}")
        if variant == "m7":
            require(counts[key] == attempts + 3, f"extra attempts {case}")
        if variant == "candidate":
            require(len(set(orders[key].values())) == 2, f"fixed control order {case}")
        measured = stats[case, "on" if variant == "candidate" else "m7"]
        gave_up = target in STREAMS and counts[key] == most_tries(target) * attempts + 3
        require(len(measured.latency) >= attempts or gave_up,
                f"insufficient overlap {case}: {len(measured.latency)} qualified, "
                f"{measured.skipped} missed, {measured.cancellations} cancelled")
    return stats


def verify_log(log, candidate, selected, count, steps=False):
    """Returns the scenarios with a graph tick over 8 ms. They fail, but the rest counts."""
    lines = log.splitlines()
    require(lines.count("DONE") == 1 and [s for s in lines if s.startswith("rows ")] == [f"rows {count}"]
            and not any(s.startswith(("FAIL", "TIMEOUT")) or s.startswith("EXPERIMENT") and not steps for s in lines),
            "incomplete, experimental or failed log")
    servers = [SERVERS.fullmatch(s) for s in lines if s.startswith("servers ")]
    require(len(servers) == 1 and servers[0], "no count of server starts")
    require(sum(bool(LATE.fullmatch(s)) for s in lines) == candidate, "late graph answers were not counted")
    require(0 < int(servers[0][1]) == int(servers[0][2]), f"{servers[0][1]} server starts for {servers[0][2]} sessions")
    found, slow = set(), []
    for line in lines:
        if not line.startswith("slices "):
            continue
        match = SLICES.fullmatch(line)
        require(match and match[1] not in found, f"malformed or duplicate slices {line}")
        found.add(match[1])
        for offset in (2, 6):
            total, over2, over8 = (int(match[offset + i]) for i in range(3))
            longest = number(match[offset + 3])
            require(total >= over2 >= over8 >= 0 and (over8 > 0) == (longest > 8), "invalid slice counts")
            if offset == 2 or candidate:
                require(total > 0 and longest > 0, "missing witness or graph samples")
            if offset == 6:
                require(candidate or (total == longest == 0), "unexpected M7 graph ticks")
                if over8:
                    slow.append(f"{match[1]}: {over8} graph tick(s) exceeded 8 ms, longest {longest:.1f}, "
                                f"beside {match[4]} of the fixed work")
    require(found == set(selected), f"wrong slice scenarios {found ^ set(selected)}")
    answers = [ANSWER.fullmatch(line) for line in lines if line.startswith("answer ")]
    require(all(answers) and len({a[1] for a in answers}) == len(answers), "malformed or duplicate calibration")
    return slow, servers[0][3], {a[1]: number(a[2]) for a in answers}


def digest_of(path):
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def load_meta(path, origin, ids, kinds=("csv", "log"), steps=False):
    """The receipt of one run: it ended well, its files are unchanged, and it was made
    by the program and the server that belong to it, those that the manifest names."""
    meta = json.loads(path.read_text(encoding="utf-8-sig"))
    run = meta["run"]
    require(meta["status"] == "complete" and "error" not in meta, f"run {meta['status']}")
    require(re.fullmatch("[0-9a-f]{32}", run) and run not in ids, "invalid or repeated run")
    ids.add(run)
    lane, program = meta["set"], meta["variant"] + ("-steps" if steps else "")
    server = f"peer-{program}" if "live-" not in lane else "pyright" if "live-py" in lane else "clangd"
    require((meta["program"], meta["servername"]) == (program, server),
            f"{lane} of {program} was made by {meta['program']} with {meta['servername']}")
    if origin:
        require(meta["manifest"].lower() == origin["digest"], "made under another manifest")
        require(meta["bench"].lower() == origin["benches"].get(meta["program"]), "made by another program")
        require(meta["server"].lower() == origin["servers"].get(meta["servername"]), "answered by another server")
    data = {}
    for ext in kinds:
        raw = path.with_suffix("." + ext).read_bytes()
        require(hashlib.sha256(raw).hexdigest() == meta[ext].lower(), f"{ext} digest mismatch")
        data[ext] = raw.decode("utf-8-sig")
    return meta, data


def load_run(path, plan, ids, fingerprints, origin=None):
    meta, data = load_meta(path, origin, ids)
    run, lane, variant, n = meta["run"], meta["set"], meta["variant"], meta["round"]
    require(lane in LANES and variant in VARIANTS and type(n) is int and 1 <= n <= plan[lane][0]
            and path.stem == f"{lane}-{variant}-r{n}-{run}", "invalid run identity")
    require(type(meta["seed"]) is int and 0 < meta["seed"] < 2**31 and meta["attempts"] == plan[lane][1], "invalid run parameters")
    named = tuple(METHODS)
    selected = meta["scenarios"].split(",") if meta["scenarios"] else [s for s in scenarios_of(lane) if s not in named]
    require(len(selected) == len(set(selected)) and set(selected) <= set(scenarios_of(lane)), "invalid scenario selection")
    # Kept for each lane, so that no part of the day favours one program.
    require(meta["position"] == 1 + ((variant == "m7") != ((n + (lane in SWAPPED)) % 2 == 1)), "order of the programs")
    slow, exe, answers = verify_log(data["log"], variant == "candidate", selected, len(data["csv"].splitlines()))
    if origin and lane != "peer":
        require(exe.lower() == origin["paths"][meta["servername"]], f"another server was started: {exe}")
    return lane, variant, n, check_pairs(data["csv"], meta, selected, fingerprints, answers), slow


def combine(parts):
    total = Stats()
    for part in parts:
        for name in ("latency", "others", "spans", "turns", "pairs"):
            getattr(total, name).extend(getattr(part, name))
        for name in ("worst", "longest", "warmest", "warmwait", "halves"):
            setattr(total, name, max(getattr(total, name), getattr(part, name)))
        for name in ("denied", "warmups", "skipped", "cancellations", "lost", "apart", "during", "cold"):
            setattr(total, name, getattr(total, name) + getattr(part, name))
        total.phases.update(part.phases)
        total.deliveries.update(part.deliveries)
    if total.denied:
        total.halves = False
    return total


@dataclass
class Verdict:
    """What failed in one row. Shared: without any graph method being the reason. Weak:
    the evidence does not decide. Near: the limits, by their texts, that more rounds may
    decide, also if the text is among the failures. Ruling: what the rules cannot
    decide and no rounds would change, so the operator has to."""
    shared: list = field(default_factory=list)
    method: list = field(default_factory=list)
    weak: list = field(default_factory=list)
    ruling: list = field(default_factory=list)
    near: set = field(default_factory=set)
    numbers: tuple = ()
    band: float = NEAR

    def clear(self, part):
        """What failed whatever more rounds would show."""
        return [text for text in getattr(self, part) if text not in self.near]

    def open(self, part):
        """More rounds may decide it: a limit is near and nothing else failed clearly."""
        return bool(self.near & ({SLOW} if part == "shared" else {OVER, OVER_ALL})) and not self.clear(part)

    def __bool__(self):
        return bool(self.shared or self.method or self.weak or self.ruling or self.near)

    def label(self):
        return ", ".join(self.clear("shared") + self.clear("method") + self.weak + self.ruling +
                         ([f"undecided within {self.band:g} ms of the limit: " + " and ".join(sorted(self.near))] if self.near else []))


def judge(lane, case, rounds, groups, cold=0):
    """The rules. Returns the verdict and the numbers of the table. cold: waits over 50 ms
    in warm-ups under the graph that no control had."""
    m7, off, on = groups
    alone = lane.startswith("live-") and case[0] == "stream" and len(on.latency) < 100
    # Without enough overlap no attempt is evidence, but each is still judged.
    a, b, c = m7.p95(), off.p95(), on.p95(alone or not on.latency)
    low = min(a, b)
    # The editor waits before it sends an edit. That time is the same in every
    # build and must not widen the tenth that is allowed for the server.
    base = low - EDIT_DELAY if case[1] == "diagnostics" else low
    limit = 2 if case[1].startswith("type-") else max(20, .1 * base)
    increase, everything = c - low, on.p95(True) - low
    n = min(len(group.latency) for group in ((m7, off) if alone else groups))
    # Typing may take 2 ms more, not 20, so its band is a tenth as wide.
    band = NEAR if limit >= 20 else NEAR / 10
    verdict = Verdict(band=band)
    if case[0] != "stream-free":
        if alone:
            verdict.ruling.append(f"no overlap, not evidence: a request came between in {len(on.latency)} of "
                                  f"{len(on.latency) + len(on.others)} attempts, 100 are needed")
        if n < 100:
            verdict.weak.append("too few")
        if lane != "peer" and case[0] not in STREAMS:
            parts, least = on.parts(), 1 if case[1] == "diagnostics" else 10
            if min(parts) < least:
                verdict.weak.append(f"fewer than {least} in part " + "+".join(str(i + 1) for i, k in enumerate(parts) if k < least)
                                    + f" of {len(parts)}")
        compared = [("shared", SLOW, b - low), ("method", OVER, increase)]
        if on.others and not alone and not (increase > limit and abs(increase - limit) > band):
            compared.append(("method", OVER_ALL, everything))
        for part, text, value in compared:
            if case[0] == DELAYED and part == "method" and limit - band < value <= limit + DELAY:
                verdict.ruling.append(text if value > limit else f"{text}, or nearly")
                continue
            if value > limit:
                getattr(verdict, part).append(text)
            elif limit - value <= band and (rounds < STARTS or n < MANY):
                verdict.near.add(text)
        if off.worst > WAIT:
            verdict.shared.append(f"wait over {WAIT} ms without the graph")
        if off.lost:
            verdict.shared.append("lost diagnostics without the graph")
        if on.worst > WAIT:
            verdict.method.append("stall")
        if on.lost:
            verdict.method.append("lost diagnostics")
        if cold:
            verdict.method.append(f"{cold} wait(s) over {WAIT} ms in warm-ups that no control had")
    verdict.numbers = a, b, c, increase, limit
    return verdict, verdict.numbers


def cold_waits(arms):
    """In each round no more warm-ups with a wait over 50 ms than in one of the controls."""
    return sum(max(0, on.cold - max(m7.cold, off.cold)) for m7, off, on in zip(*arms))


def decide(lane, case, rounds, arms):
    """Judges all rounds together. rounds: all, attempts in each, planned at first.
    More rounds decide only what the first ones left open: each clear failure of those
    stays, whatever another limit does."""
    pooled = [combine(parts) for parts in arms]
    verdict, numbers = judge(lane, case, rounds[0], pooled, cold_waits(arms))
    first = rounds[2]
    if first < rounds[0]:
        initial = [parts[:first] for parts in arms]
        before, _ = judge(lane, case, first, [combine(parts) for parts in initial], cold_waits(initial))
        for part in ("shared", "method"):
            for text in before.clear(part):
                verdict.near.discard(text)
                if text not in getattr(verdict, part):
                    getattr(verdict, part).append(f"{text} in the first {first} rounds")
    return verdict, numbers, pooled


HEAD = ("Lane", "Scenario", "Command", "Counted M7/off/on", "No overlap", "Cancelled", "Tries per counted",
        "Counted in each part", "p95 M7/off/on", "p95 of all tries", "Increase/limit", "95% range of the increase",
        "Above control + limit M7/off/on", "Longest wait M7/off/on", "Longest warm-up, wait", "Delivery", "Result")


def print_row(lane, case, groups, verdict, numbers):
    m7, off, on = groups
    a, b, c, increase, limit = numbers
    label = verdict.label() or "pass"
    if verdict.ruling:
        label += ", needs a ruling"
    if case[0] == "stream-free":
        label = f"shown only, never judged, at most {FREE} attempts in each round"
    if m7.lost + off.lost + on.lost:
        label += f" (none within {LOST // 1000} s: {m7.lost}/{off.lost}/{on.lost})"
    if on.apart:
        label += f" ({on.apart} wait(s) over {WAIT} ms ended before graph work began)"
    if on.tries() > MANY_TRIES:
        label += f" ({on.tries():.0f} tries for each counted attempt, the bench gives up at {most_tries(case[0])})"
    if on.turns:
        turns = sorted(on.turns)
        late = sum(t >= LOST for t in turns)
        label += f" (the graph's first answer {turns[len(turns) // 2]:.0f} ms after a change, at most {turns[-1]:.0f}" + \
            (f", none in {late} cases)" if late else ")")
    over = "/".join(str(sum(v > min(a, b) + limit for v in group.latency + group.others)) for group in groups)
    first, last = increase_range(m7, off, on, f"{lane} {case[0]} {case[1]}")
    warm = max(group.warmest for group in groups), max(group.warmwait for group in groups)
    print("| " + " | ".join([
        lane, *case, "/".join(str(len(group.latency)) for group in groups), str(on.skipped), str(on.cancellations),
        f"{on.tries():.1f}", "/".join(map(str, on.parts())) + (" (halves)" if on.halves else "") if lane != "peer" and case[0] not in STREAMS else "",
        f"{a:.3f}/{b:.3f}/{c:.3f}", f"{on.p95(True):.3f}", f"{increase:.3f}/{limit:.3f}", f"{first:.1f} to {last:.1f}", over,
        f"{m7.longest:.1f}/{off.longest:.1f}/{on.longest:.1f}", f"{warm[0]:.1f}, {warm[1]:.1f}",
        str(dict(on.deliveries)), label]) + " |")


def table(head):
    print("| " + " | ".join(head) + " |")
    print("|" + " --- |" * len(head))


def sign_test(pairs):
    """Pairs with a wait over 50 ms on one side only: with the graph off, with it on,
    and the chance of so many or more with it on if it made no difference."""
    off, on = sum(a and not b for a, b in pairs), sum(b and not a for a, b in pairs)
    total = off + on
    return off, on, sum(math.comb(total, i) for i in range(on, total + 1)) / 2 ** total


def report(directory, plan=None):
    """Judges the whole campaign. See the head of this file for the result."""
    problems, shared = [], []
    origin, steps, lanes, plan_problems, rulings, what = read_origin(directory, plan)
    problems += plan_problems
    groups, ids, fingerprints, late, asked = {}, set(), set(), 0, 0
    manifests = set(directory.glob("*.json")) - {directory / name for name in PLANS}
    for path in sorted(directory.iterdir()):
        if path.suffix in (".csv", ".log") and path.with_suffix(".json") not in manifests:
            if path.name not in ("trace-m7.log", "trace-off.log", "trace-graph.log"):
                problems.append(f"orphan evidence {path.name}")
    for path in sorted(manifests):
        try:
            lane, variant, n, run, slow = load_run(path, lanes, ids, fingerprints, origin)
            shared += [f"{lane} round {n}, {text}" for text in slow]
            for count in LATE.finditer(path.with_suffix(".log").read_text(encoding="utf-8-sig")):
                late += int(count[1])
                asked += int(count[2])
            for (case, arm), stats in run.items():
                key = lane, case, arm, n
                require(key not in groups, f"duplicate round {key}")
                groups[key] = stats
        except (OSError, ValueError, TypeError, KeyError, AttributeError, OverflowError) as error:
            problems.append(f"{path.name}: {error}")
    if what == "main":
        print("## Commands\n")
        table(HEAD)
    elif manifests:
        problems.append(f"{len(manifests)} runs of the other campaign")
    results = {}
    for lane in LANES if what == "main" else ():
        rounds = lanes[lane][0]
        for case in cases(lane, scenarios_of(lane)):
            arms = []
            for arm in ("m7", "off", "on"):
                missing = [n for n in range(1, rounds + 1) if (lane, case, arm, n) not in groups]
                if missing:
                    problems.append(f"{lane} {case} {arm} missing rounds {missing}")
                else:
                    arms.append([groups[lane, case, arm, n] for n in range(1, rounds + 1)])
            if len(arms) < 3:
                continue
            verdict, numbers, pooled = decide(lane, case, lanes[lane], arms)
            print_row(lane, case, pooled, verdict, numbers)
            results[lane, case] = verdict, pooled
    halves = [f"{lane} {case[0]} {case[1]}" for (lane, case), (_, pooled) in results.items() if pooled[2].halves]
    if halves:
        print("\nJudged in halves instead of quarters, because the calibration before the first attempt found an answer "
              f"in under 1 ms: {', '.join(halves)}.")
    denied = [f"{lane} {case[0]} {case[1]}" for (lane, case), (_, pooled) in results.items() if pooled[2].denied]
    if denied:
        print("\nThe calibration said under 1 ms, but the measured answers took longer. So these need every quarter: "
              f"{', '.join(denied)}.")
    print_waits(results)
    rulings += find_rulings(results)
    if what == "main":
        print(f"\nGraph answers that came later than the product's limit of 5 s: {late} of {asked}. The bench waits 30 s for them, and one that "
              "takes longer fails its run.")
    if late:
        rulings.append(f"graph: {late} of {asked} answers came later than the product's limit of 5 s. There they would be timeouts, so gaps in the graph.")
    repeat = print_methods(results, problems, shared) if what == "main" else []
    for title, part in ((("## Graph ticks, step by step", ticks), ("## Rename dialog without a graph", dialogs),
                        ("## Memory of large replies", memory)) if what == "main" else (("## Files changed by other programs", files),
                        ("## Typing in the main form while files change", form))):
        folder = {ticks: "steps", dialogs: "dialog", memory: "memory", files: "files", form: "form"}[part]
        print(f"\n{title}\n")
        weak, failed, *more = part(directory / folder, origin)
        rulings += more[0] if more else []
        problems += [f"{folder}/{text}" for text in weak]
        shared += [f"{folder}: {text}" for text in failed]
    print_origin(origin, steps)
    print("\n## Not covered by this campaign\n")
    for text in NOT_COVERED:
        print(f"- {text}")
    print("\n## Verdict\n")
    for text in rulings:
        print(f"RULING NEEDED {text}")
    for text in problems:
        print(f"FAIL {text}")
    for text in shared:
        print(f"FAIL {text}")
    methods = sum(bool(v.clear("method")) for (lane, _), (v, _) in results.items() if lane != "peer")
    print(f"\nEvidence problems: {len(problems)}, failed shared parts: {len(shared)}, failed rows of graph methods: {methods}, "
          f"open rulings: {len(rulings)}")
    if repeat:
        print(f"Not decided yet: {', '.join(repeat)}. Repeat these lanes until they have 10 rounds:\n"
              f"  qualify-isolation.ps1 -OutputDir <this folder> -Repeat {','.join(repeat)} ...")
    print(f"This is the verdict of the {PARTS[what]} alone. The overall one needs both campaigns: "
          "qualify-isolation.ps1 -OutputDir <main campaign> -With <campaign for changed files>")
    if problems or shared or repeat:
        print("Result 1: FAILED or not complete. The gate stays closed.")
        return 1
    if methods:
        print("Result 3: the evidence is complete and all shared parts passed, but the table above names methods that are "
              "not eligible.\n**This does not open the gate.** The contract requires a review of the architecture in this case.")
        return 3
    if rulings:
        print("Result 4: no row failed, but the operator has to rule on the rows at the top of this verdict.\n"
              "**This does not open the gate.**")
        return 4
    print("Result 0: every required row passed. This does not open the gate by itself: an independent review and the operator decide.")
    return 0


def overall(directory, other):
    """Both campaigns together. They must be of the same commit, programs and servers."""
    codes, manifests, problems = [], [], []
    for folder, part in ((directory, "main"), (other, "files")):
        print(f"# {PARTS[part].capitalize()}\n")
        codes.append(report(folder))
        try:
            require(json.loads((folder / "plan.json").read_text(encoding="utf-8-sig"))["part"] == part, f"not the {PARTS[part]}")
            manifests.append(read_manifest(folder)["text"])
        except ERRORS as error:
            problems.append(f"{folder.name}: {error}")
        print()
    if len(manifests) == 2:
        a, b = manifests
        for key in ("commit", "source_tree", "tests_tree", "scripts_tree", "m7_commit", "m7_tree", "hidden_desktop", "benches",
                    "windows", "processor", "fpc"):
            if a[key] != b[key]:
                problems.append(f"the two campaigns have another {key}")
        if tied(a) != tied(b):
            problems.append("the two campaigns have other programs or servers")
    print("# Overall verdict\n")
    for text in problems:
        print(f"FAIL {text}")
    code = 1 if problems or 1 in codes else 3 if 3 in codes else 4 if 4 in codes else 0
    print(f"Result {code}: the main campaign ended with {codes[0]}, the one for changed files with {codes[1]}. This does not open the gate.")
    return code


def find_rulings(results):
    """Rows that the rules cannot decide and more rounds would not change, with what else
    is known."""
    found = []
    for (lane, case), (verdict, pooled) in results.items():
        if not verdict.ruling:
            continue
        if case[0] == DELAYED:
            a, b, c, increase, limit = verdict.numbers
            found.append(
                f"{lane} {case[0]} {case[1]}: {', '.join(verdict.ruling)}. p95 M7/off/on {a:.1f}/{b:.1f}/{c:.1f} ms, increase {increase:.1f} "
                f"where {limit:.1f} is allowed, longest wait {pooled[0].longest:.1f}/{pooled[1].longest:.1f}/{pooled[2].longest:.1f} ms. "
                f"The peer cannot be interrupted for {DELAY} ms, so up to {DELAY} ms over the limit are its own and only they are left to "
                "the ruling. The contract names peer work delayed behind a graph query as a workload.")
            continue
        others = [(v, p[2]) for (where, c), (v, p) in results.items()
                  if where == lane and c[1] == "diagnostics" and c[0] not in STREAMS]
        failed = sum(bool(v) for v, _ in others)
        found.append(
            f"{lane} {case[0]} {case[1]}: {verdict.ruling[0]}. " + (
                "The product sends Pyright no request between a change and its diagnostic, for up to 3 s. "
                if lane == "live-py-0" else
                "clangd has the diagnostic ready about when the product's pause after the input ends. ") + (
                f"The {len(others)} diagnostics rows of single methods in this lane do have a graph request written between "
                f"the change and the diagnostic, in {sum(on.during for _, on in others)} of "
                f"{sum(len(on.latency) for _, on in others)} counted attempts, but with the pauses of the test bench, not of "
                f"the product. " + (f"{failed} of them did not pass." if failed else "All of them passed.") if others else "No other row covers it."))
    return found


def print_waits(results):
    """Facts for the operator. They change no verdict."""
    found = [(lane, case, *sign_test(pooled[2].pairs), len(pooled[2].pairs), pooled) for (lane, case), (_, pooled) in results.items()
             if max(pooled[1].worst, pooled[2].worst) > WAIT and case[0] not in DIAGNOSTIC]
    if not found:
        return
    print(f"\n## Waits over {WAIT} ms\n\nEvery row here failed. The comparison is fixed beforehand and only informs the ruling: "
          "pairs with such a wait on one side only, and the chance of so many or more under the graph if it made no "
          "difference (exact sign test, one-sided).\n")
    table(("Lane", "Scenario", "Command", "Pairs", "Only without the graph", "Only with it", "Chance", "Longest M7/off/on"))
    for lane, case, off, on, chance, pairs, pooled in found:
        print(f"| {lane} | {case[0]} | {case[1]} | {pairs} | {off} | {on} | {chance:.4f} | "
              f"{pooled[0].longest:.1f}/{pooled[1].worst:.1f}/{pooled[2].worst:.1f} |")


def print_methods(results, problems, shared):
    """One line for each server and method. Returns the lanes that need more rounds."""
    print("\n## Methods that a server may be asked for\n\nA method is eligible for a server only if every row passed.\n")
    table(("Server", "Method", "Eligible", "Failing rows"))
    repeat = []
    for lane in LANES:
        lines = defaultdict(list)
        for (where, case), (verdict, _) in results.items():
            if where != lane or case[0] in DIAGNOSTIC:
                continue
            name = f"{case[0]} {case[1]}"
            if lane == "peer":
                clear = verdict.clear("method") + verdict.clear("shared")
                shared += [f"peer {name}: {text}" for text in clear]
                problems += [f"peer {name}: {text}" for text in verdict.weak]
                if verdict.near and not clear:
                    print(f"| peer | {name} | undecided | {verdict.label()} |")
                    if lane not in repeat:
                        repeat.append(lane)
                continue
            shared += [f"{lane} {name}: {text}" for text in verdict.clear("shared")]
            problems += [f"{lane} {name}: {text}" for text in verdict.weak]
            lines[ASKED[case[0]]].append((name, verdict))
        for method, found in lines.items():
            # A row at its limit decides nothing if another one failed clearly.
            clear = [f"{name} ({', '.join(v.clear('method'))})" for name, v in found if v.clear("method")]
            near = [f"{name} ({v.label()})" for name, v in found if not v.clear("method") and (v.open("method") or v.open("shared"))]
            if (any(v.open("shared") for _, v in found) or not clear and any(v.open("method") for _, v in found)) \
                    and lane not in repeat:
                repeat.append(lane)
            state = "not eligible" if clear else "undecided" if near else "eligible"
            if state == "eligible" and any(v.ruling for _, v in found):
                state = "ruling needed"
            if any(v.weak or v.shared for _, v in found) and state == "eligible":
                state = "undecided"
            print(f"| {lane} | {method} | {state} | {'; '.join(clear + near + [f'{name} ({v.label()})' for name, v in found if v.ruling]) or '-'} |")
    return repeat


def read_origin(directory, plan):
    """Plan, manifest and steps. All belong to the evidence, so each gap is a problem."""
    problems, lanes = [], {lane: (*ENOUGH[lane], ENOUGH[lane][0]) for lane in LANES}
    origin, steps, planned, most, rulings, part = None, [], [], OTHERS, [], "main"
    try:
        origin = read_manifest(directory)
    except (OSError, ValueError, TypeError, KeyError) as error:
        problems.append(f"manifest.json: {type(error).__name__} {error}")
    try:
        text = read_plan(directory, plan or directory / "plan.json", origin)
        planned, most, part = text["steps"], text["others_most"], text["part"]
        require(part in PARTS, "a plan for something else")
        require(0 < most <= OTHERS, "the plan allows too much other work")
        require(part == "main" or text["files"] == FILE_PLAN, "the plan has other rounds for the changed files")
        for lane in LANES if part == "main" else ():
            rounds, attempts, first = (text["lanes"][lane][name] for name in ("rounds", "attempts", "first"))
            require(ENOUGH[lane][0] <= first <= rounds <= 10 and attempts >= ENOUGH[lane][1], f"the plan has too little of {lane}")
            lanes[lane] = rounds, attempts, first
    except (OSError, ValueError, TypeError, KeyError) as error:
        problems.append(f"plan.json: {type(error).__name__} {error}")
    try:
        steps, found, rulings = read_steps(directory, planned, most)
        problems += found
        for some, more in zip((problems, rulings), discarded(directory, steps, planned, lanes, origin)):
            some += more
        if part == "files" and origin:
            numbers = [n for n, step in enumerate(planned, 1) if step["name"] == "files-report"]
            require(len(numbers) == 1, "the plan needs one changed-files report step")
            n = numbers[0]
            log = f"logs/{n}-files-report.log"
            end = next((r for r in steps if r["event"] == "end" and r["step"] == n and r["valid"]), None)
            require(end and log in end["files"], f"the changed-files report step did not record {log}")
            require(digest_of(directory / log) == end["files"][log].lower(), f"{log} changed after its step")
            origin["files_report"] = directory / log
    except (OSError, ValueError, TypeError, KeyError, IndexError) as error:
        problems.append(f"steps.jsonl: {type(error).__name__} {error}")
    try:
        if part != "main":
            return origin, steps, lanes, problems, rulings, part
        traces = [(directory / f"trace-{name}.txt").read_bytes() for name in ("m7", "off", "graph")]
        require(len(set(traces)) == 1 and traces[0].count(b"\n") > 100, "the editor's traffic differs")
    except (OSError, ValueError) as error:
        problems.append(f"traces: {error}")
    return origin, steps, lanes, problems, rulings, part


def read_plan(directory, path, origin):
    """The manifest knows the plan of the beginning. More rounds may be added to that one,
    nothing else may change."""
    text = json.loads(path.read_text(encoding="utf-8-sig"))
    first = directory / "plan-first.json"
    begun = first if first.exists() else path
    if origin:
        require(digest_of(begun) == origin["text"]["plan"].lower(), f"{begun.name} is not the plan of the manifest")
    if begun == first:
        old = json.loads(first.read_text(encoding="utf-8-sig"))
        require(text["steps"][:len(old["steps"])] == old["steps"] and all(text[key] == old[key] for key in ("part", "others_most", "files"))
                and all(text["lanes"][lane][name] == value or name == "rounds" and text["lanes"][lane][name] > value
                        for lane, parts in old["lanes"].items() for name, value in parts.items()), "the plan was changed, not extended")
    return text


def tied(text):
    """The programs and servers that a preparation belongs to."""
    return {"benches": text["benches"], "servers": {name: server["hash"] for name, server in text["servers"].items()}}


def read_manifest(directory):
    raw = (directory / "manifest.json").read_bytes()
    text = json.loads(raw.decode("utf-8-sig"))
    for name in ("commit", "source_tree", "tests_tree", "scripts_tree", "m7_commit", "m7_tree", "windows", "processor", "power",
                 "fpc", "python", "hidden_desktop", "plan"):
        require(isinstance(text[name], str) and text[name], f"no {name}")
    require(text["m7_commit"] == CONTROL, f"the control is {text['m7_commit']}, not the finished M7")
    require(bool(re.fullmatch("[0-9a-f]{32}", text["build_slot"])), "invalid qualification build slot")
    regressions = text["regressions"]
    require(regressions["result"] == "ALL PASSED", f"regressions: {regressions['result']}")
    require(regressions["commit"] == text["commit"], "regressions of another commit")
    require(regressions["trees"] == [text["source_tree"], text["tests_tree"], text["scripts_tree"]], "regressions of another state")
    for name, value in text["benches"].items():
        require(digest_of(directory / "bench" / f"{name}.exe") == value.lower(), f"bench/{name}.exe is not the one of the manifest")
    require(set(text["benches"]) == {"m7", "candidate", "candidate-steps", "files-m7", "files-candidate"}, "benches")
    for name in ("clangd", "node", "pyright"):
        require(all(text["servers"][name][key] for key in ("path", "version", "hash")), f"no {name}")
    for key, value in tied(text).items():
        require(regressions[key] == value, f"regressions with other {key}")
    return {"text": text, "digest": hashlib.sha256(raw).hexdigest(),
            "benches": {name: value.lower() for name, value in text["benches"].items()},
            # The peer is the bench itself. Pyright is Node and a package.
            "servers": {"clangd": text["servers"]["clangd"]["hash"].lower(), "pyright": text["servers"]["pyright"]["hash"].lower(),
                        **{f"peer-{name}": value.lower() for name, value in text["benches"].items()}},
            "paths": {"clangd": text["servers"]["clangd"]["path"].lower(), "pyright": text["servers"]["node"]["path"].lower()}}


# The only failure of a step that is one of timing alone: the bench met too few answers
# that were under way. Whatever else is said, or nothing, is a failure of the program.
TIMING = re.compile(r"FAIL insufficient overlap \S+ \S+: \d+ of \d+(?: in \d+ tries)?")
REPEATS = 2  # how often a step that failed so may be run again
CUT = "it was cut off"


def read_records(directory):
    records = []
    for line in (directory / "steps.jsonl").read_text(encoding="utf-8-sig").splitlines():
        try:
            records.append(json.loads(line))
        except ValueError:
            records.append({"event": "torn"})  # power was lost while it was written
    return records


def runs_in(step):
    """How many runs a step makes, by the plan."""
    name, arguments = step["name"], step.get("arguments", [])
    rounds = int(arguments[arguments.index("-Rounds") + 1]) if "-Rounds" in arguments else 1
    if name == "memory":
        return 2 * len(MEMORY) + len(MEMORY_ALONE)
    for start, runs in (("files-", 4 * rounds), ("form-", 3 * rounds), ("dialog-", 2 * rounds), ("ticks", 1)):
        if name.startswith(start):
            return runs
    return 2


def look_at(directory, names, step):
    """What the receipts and logs of one attempt say, without any trust in its step:
    fail, or timing if that alone failed it, whole if all its runs ended well, part if
    some did, none. Also the longest time and wait, and the receipts that are complete.
    What cannot be told is a failure."""
    kinds, longest, waits, good = set(), 0, 0, []
    named = set(names)
    receipts = [n for n in names if n.endswith(".manifest.json") or
                n.endswith(".json") and n[:-5] + ".manifest.json" not in named and not n.startswith("logs/")]
    bases = {n.removesuffix(".json").removesuffix(".manifest") for n in receipts}
    if any(n.endswith((".log", ".csv")) and not n.startswith("logs/")
           and n.rsplit(".", 1)[0].removesuffix(".writer") not in bases for n in names):
        kinds.add("fail")
    for name in receipts:
        base = name.removesuffix(".json").removesuffix(".manifest")
        try:
            receipt = json.loads((directory / name).read_text(encoding="utf-8-sig"))
            log = (directory / f"{base}.log").read_text(encoding="utf-8-sig", errors="replace").splitlines() if f"{base}.log" in named else []
            said = [line for line in log if line.startswith(("FAIL", "TIMEOUT"))]
            for row in ((directory / f"{base}.csv").read_text(encoding="utf-8-sig").splitlines() if f"{base}.csv" in named else []):
                cells = row.split(",")
                if len(cells) not in (12, 48):
                    continue  # the last line of a run that was cut off
                took, wait = (float(cells[i]) for i in ((10, 11) if len(cells) == 48 else (7, 8)))
                longest, waits = max(longest, took), max(waits, wait)
                if len(cells) == 48 and cells[6] == "diagnostics" and took >= LOST:
                    kinds.add("fail")
            if name.endswith(".manifest.json") and f"{base}.json" in named:
                result = json.loads((directory / f"{base}.json").read_text(encoding="utf-8-sig"))
                longest = max([longest, *(v for op in FILE_OPS for v in result[op])])
                waits = max([waits, *result["stalls"]])
            if receipt["status"] == "complete":
                for key, ext in (("csv", "csv"), ("log", "log"), ("result", "json"), ("writer", "writer.log")):
                    if key in receipt:
                        require(digest_of(directory / f"{base}.{ext}") == receipt[key].lower(), "changed")
                require(not said, "failed and complete")
                good.append(name)
                kinds.add("good")
            elif receipt["status"] == "failed":
                timing = (receipt.get("exit") == 1 and said and all(map(TIMING.fullmatch, said))
                          and any(line.startswith("rows ") for line in log) and "DONE" not in log)
                kinds.add("timing" if timing else "fail")
            else:
                require(receipt["status"] == "started" and not said, "failed")
        except ERRORS:
            kinds.add("fail")
    kind = next((k for k in ("fail", "timing") if k in kinds), "part" if good else "none")
    if kind == "part" and len(good) == len(receipts) == runs_in(step):
        kind = "whole"
    return kind, longest, waits, good


def attempt(directory, number_):
    """For qualify-isolation.ps1: of which kind the attempt is that no record names yet."""
    plan = json.loads((directory / "plan.json").read_text(encoding="utf-8-sig"))
    known = {name for r in read_records(directory) if r["event"] == "end" and r["valid"] for name in r["files"]}
    names = [path.relative_to(directory).as_posix() for path in directory.rglob("*") if path.is_file()]
    names = [n for n in names if n not in known and n not in PLANS and not n.startswith("aside/") and "/cfg-" not in f"/{n}"
             and n.endswith((".json", ".csv", ".log"))]
    return look_at(directory, sorted(names), plan["steps"][number_ - 1])[0]


def discarded(directory, records, planned, lanes, origin):
    """The attempts that do not count, each looked at again. Other work beside a step
    excuses only timing, and that at most twice. All else stays a failure."""
    problems, rulings, table_, times, seen = [], [], [], Counter(), set()
    for i, record in enumerate(records):
        if record["event"] != "aside":
            continue
        step, folder = planned[record["step"] - 1], record["folder"]
        seen.add(folder)
        if step["name"].startswith("report"):
            continue  # it only judges, and the next one judged the same
        before = next((r for r in reversed(records[:i]) if r["event"] in ("begin", "end") and r["step"] == record["step"]), None)
        end = before if before and before["event"] == "end" else None
        what = f"step {record['step']} {step['name']}, attempt in {folder}"
        files_ = (end or record).get("files")
        if not isinstance(files_, dict) or len(files_) != record["count"] or not (re.fullmatch(r"aside/[\w-]+", folder)) or any(
                not (directory / folder / n).is_file() or digest_of(directory / folder / n) != h.lower() for n, h in files_.items()):
            problems.append(f"{what}: its files are not there or changed, so nobody can tell why it failed")
            continue
        kind, longest, waits, good = look_at(directory / folder, sorted(files_), step)
        code, load = (end["exit"], end["load_others"]) if end else (None, None)
        facts = (f"exit code {'none, cut off' if code is None else code}, load of others {'unknown' if load is None else f'{load}%'}, "
                 f"longest time {longest:.1f} ms, longest wait {waits:.1f} ms")
        table_.append((record["step"], step["name"], record["why"], facts, kind, folder))
        if end is None:
            if kind in ("fail", "timing", "whole"):
                problems.append(f"{what}: it was cut off after its receipt, so it counts and must not be repeated ({kind}), {facts}")
            elif kind == "part":
                rulings.append(f"{what}: it was cut off after {len(good)} complete run(s) and repeated. {facts}")
            continue
        if end["left_running"]:
            problems.append(f"{what}: it left {end['left_running']} process(es) running, {facts}")
        elif code and kind == "timing":
            times[record["step"]] += 1
            if times[record["step"]] > REPEATS:
                problems.append(f"{what}: repeated more than {REPEATS} times after a failure, {facts}")
            else:
                rulings.append(f"{what}: it failed, only on timing, beside a disturbance ({record['why']}) and was repeated. {facts}")
        elif code or kind in ("fail", "timing"):
            problems.append(f"{what}: it failed and not only on timing, whatever ran beside it. {facts}")
        elif step["name"].startswith("files-"):
            rulings.append(f"{what}: it was repeated. Its messages and positions were not checked. {facts}")
        else:
            for name in good:
                path = directory / folder / name
                try:
                    if "/" not in name:
                        *_, found, _ = load_run(path, lanes, set(), set(), origin)
                        require(not any(group.lost for group in found.values()), "lost diagnostics")
                    elif name.startswith("form/"):
                        form_run(path.parent, path, origin, set(), {})
                except ERRORS as error:
                    problems.append(f"{what}: {name}: {error}")
    for folder in sorted(p for p in directory.glob("aside/*") if p.is_dir()):
        name = f"aside/{folder.name}"
        if name not in seen:
            rulings.append(f"{name}: no record names it. The campaign was cut off while it moved files there")
            left = sorted(p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.suffix in (".json", ".csv", ".log"))
            if look_at(folder, left, {"name": ""})[0] in ("fail", "timing"):
                problems.append(f"{name}: a failed attempt that no record names")
    if table_:
        print("\n## Attempts that do not count\n")
        table(("Step", "Name", "Why", "What it showed", "Kind", "Folder"))
        for line in table_:
            print("| " + " | ".join(map(str, line)) + " |")
    return problems, rulings


def check_step_runs(directory, step, names):
    """A step owns exactly its planned runs, including both halves of its comparison."""
    name, arguments = step["name"], step["arguments"]
    rounds = range(1, 1 + int(arguments[arguments.index("-Rounds") + 1])) if "-Rounds" in arguments else range(1, 2)
    receipts = [p for p in names if p.endswith(".json") and not p.startswith("logs/")
                and (not p.startswith("files/") or p.endswith(".manifest.json"))]
    found = []
    for path in receipts:
        if path.startswith("files/"):
            found.append((path,))
        else:
            meta = json.loads((directory / path).read_text(encoding="utf-8-sig"))
            require(meta["status"] == "complete", f"step {name} owns an incomplete run")
            found.append((Path(path).parent.as_posix(), meta["set"], meta.get("condition", meta["variant"]),
                          meta["round"], meta.get("scenarios", "") or ""))
    lane = re.fullmatch(r"(peer|live-(?:cpp|c|py)-[01](?:-product)?)(-methods)?-(\d+)", name)
    case = re.fullmatch(r"(form|files)-(cpp|py)-([a-z]+)", name)
    if name == "memory":
        expected = {("memory", c, "candidate", 1, "") for c in (*MEMORY, *(k + "-graph" for k in MEMORY), *MEMORY_ALONE)}
    elif name == "ticks":
        expected = {("steps", "peer", "candidate", 1, "")}
    elif name in ("dialog-peer", "dialog-cpp"):
        label = "dialog-live-cpp-0" if name == "dialog-cpp" else name
        expected = {("dialog", label, variant, n, "rename-dialog") for variant in VARIANTS for n in rounds}
    elif lane and lane[1] in LANES:
        scenarios = arguments[arguments.index("-Scenarios") + 1] if "-Scenarios" in arguments else ""
        require(bool(scenarios) == bool(lane[2]), f"step {name} selects the wrong scenarios")
        if "-ProductLimit" in arguments and not scenarios:
            scenarios = "references,edit-references"
        expected = {(".", lane[1], variant, int(lane[3]), scenarios) for variant in VARIANTS}
    elif case and case[1] == "form" and case[3] in FORM:
        expected = {("form", f"form-live-{case[2]}-{case[3]}", condition, n, "")
                    for condition in FORM_CONDITIONS for n in rounds}
    elif case and case[1] == "files" and case[3] in FILES:
        expected = {(f"files/{case[2]}-{case[3]}-{condition}-r{n}.manifest.json",)
                    for condition in CONDITIONS for n in rounds}
    else:
        require(name == "files-report" or re.fullmatch(r"report(?:-[0-9]+)?", name), f"unknown planned step {name}")
        expected = set()
    require(len(found) == len(expected) and set(found) == expected, f"step {name} does not own exactly its planned runs")


def read_steps(directory, planned, most=OTHERS):
    """Every step of the plan ended once, in order, well, and on a machine that stayed
    awake, on mains power and without other work. Its files are still the same. The last
    is this report."""
    records, problems, rulings = read_records(directory), [], []
    ends = {r["step"]: r for r in records if r["event"] == "end" and r["valid"]}
    require(len(ends) == sum(r["event"] == "end" and r["valid"] for r in records), "a step ended twice")
    require(list(ends) == sorted(ends), "steps out of order")
    steps = [{"name": "preparation"}] + planned
    current, pending = 0, None
    for record in records:
        event = record["event"]
        if event not in ("begin", "end", "aside"):
            continue
        number_ = record["step"]
        require(type(number_) is int and 0 <= number_ < len(steps), "invalid step number")
        if number_ > current and current < len(steps):
            raise ValueError(f"step {current} {steps[current]['name']} did not end before step {number_}")
        require(number_ == current, "step records out of order")
        if event in ("begin", "end"):
            require(record["name"] == steps[number_]["name"], f"step {number_} is not that of the plan")
        if event == "begin":
            require(pending is None, f"step {number_} began again without closing its earlier attempt")
            pending = record
        elif event == "end":
            require(pending and pending["event"] == "begin", f"step {number_} ended without a beginning")
            require(type(record["valid"]) is bool and type(record["exit"]) is int, f"step {number_} has an invalid end")
            pending = None if record["valid"] else record
            current += int(record["valid"])
        else:
            require(pending is not None, f"step {number_} set an unknown attempt aside")
            if pending["event"] == "end":
                require(record.get("files") == pending["files"], f"step {number_} set different files aside")
            pending = None
    if pending and (pending["event"] == "end" or current < len(planned)):
        problems.append(f"step {current} {steps[current]['name']} did not end or was not set aside")
    known = {}
    for number_, step in enumerate(steps):
        end = ends.get(number_)
        if end is None:
            if number_ < len(planned):
                problems.append(f"step {number_} {step['name']} did not end")
            continue
        require(end["name"] == step["name"], f"step {number_} is not that of the plan")
        if end["exit"] and not (step["name"].startswith("report") and end["exit"] in (1, 3, 4)):
            problems.append(f"step {number_} {step['name']} failed with exit code {end['exit']}")
        require(not known.keys() & end["files"].keys(), f"step {number_} claims evidence already recorded")
        known.update(end["files"])
        if number_:
            if not end["exit"]:
                check_step_runs(directory, step, end["files"])
            if end.get("why"):
                problems.append(f"step {number_} {step['name']} counts although {end['why']}")
            if end.get("by") == "receipts":
                kind, longest, waits, _ = look_at(directory, sorted(end["files"]), step)
                if not end["exit"]:
                    require(kind == "whole", f"step {number_} was cut off and is not complete")
                    rulings.append(f"step {number_} {step['name']}: cut off after its last receipt, so it counts by its receipts. "
                                   f"The load beside it is unknown, longest time {longest:.1f} ms, longest wait {waits:.1f} ms")
                continue
            if end["left_running"]:
                problems.append(f"step {number_} {step['name']} left {end['left_running']} process(es) running: {end['left_names']}")
            if end["others"]:
                problems.append(f"other work beside step {number_} {step['name']}: {', '.join(end['others'])}")
            if not step["name"].startswith("report") and number(end["load_others"]) > most:
                problems.append(f"other work took {end['load_others']}% of the machine during step {number_} {step['name']}, more than {most}")
    require(planned, "no steps in the plan")
    for name, value in known.items():
        path = directory / name
        if not path.is_file():
            problems.append(f"{name} is missing")
        elif digest_of(path) != value.lower():
            problems.append(f"{name} changed after its step")
    prep_log = "logs/0-regressions.log"
    if 0 in ends:
        require(prep_log in ends[0]["files"], "no regression log recorded by preparation")
        lines = (directory / prep_log).read_text(encoding="utf-8-sig", errors="replace").splitlines()
        require(lines and lines[-1] == "ALL PASSED" and not any(line.lstrip().startswith("FAIL") for line in lines), "the regression log did not pass")
    for path in directory.rglob("*"):
        if path.suffix in (".csv", ".log", ".json") and path.is_file():
            name = path.relative_to(directory).as_posix()
            if name not in known and name not in PLANS and not name.startswith(("aside/", "logs/")) \
                    and not any(part.startswith("cfg-") for part in name.split("/")):
                problems.append(f"{name} belongs to no step")
    return records, problems, rulings


def print_origin(origin, steps):
    print("\n## Origin and course\n")
    if origin:
        text = origin["text"]
        print(f"Commit {text['commit']}, control {text['m7_commit']}. {text['windows']}, {text['processor']}, {text['power']}. "
              f"clangd {text['servers']['clangd']['version']}, Pyright {text['servers']['pyright']['version']}, "
              f"Node {text['servers']['node']['version']}, Free Pascal {text['fpc']}.\n")
    for r in steps:
        if r["event"] == "torn":
            print("- A record of a step was cut off, probably by a loss of power.")
        elif r["event"] == "aside":
            print(f"- Step {r['step']} was run again because {r['why']}. What it had left, {r['count']} file(s), is kept in {r['folder']}.")
        elif r["event"] == "end" and not r["valid"]:
            print(f"- Step {r['step']} {r['name']} does not count: {r['why']}.")
        elif r["event"] == "extended":
            print(f"- {r['time']}: more rounds were planned for {r['lanes']}. All rounds count.")
    ends = [r for r in steps if r["event"] == "end" and r["step"]]
    if ends:
        print()
        table(("Step", "Name", "Seconds", "Processor load, %", "Of other work, %", "Other or left workers", "Counts"))
    for r in ends:
        print(f"| {r['step']} | {r['name']} | {r.get('seconds')} | {r.get('load_mean')} | {r.get('load_others')} | "
              f"{', '.join([*(r.get('others') or []), r.get('left_names') or '']).strip(', ') or '-'} | {'yes' if r['valid'] else 'no'} |")


def runs_of(directory):
    """The receipts of a folder, and what lies there without one."""
    receipts = sorted(directory.glob("*.json")) if directory.is_dir() else []
    problems = [] if receipts else ["no runs"]
    if directory.is_dir():
        problems += [f"orphan evidence {p.name}" for p in sorted(directory.iterdir())
                     if p.suffix in (".csv", ".log") and p.with_suffix(".json") not in receipts]
    return receipts, problems


def ticks(directory, origin=None):
    """The peer matrix with a clock in each step of a graph tick."""
    receipts, problems = runs_of(directory)
    failed, ids, seen = [], set(), 0
    for path in receipts:
        try:
            meta, data = load_meta(path, origin, ids, steps=True)
            require(meta["set"] == "peer" and meta["variant"] == "candidate" and not meta["scenarios"], "not the whole peer matrix")
            slow, *_ = verify_log(data["log"], True, PEER, len(data["csv"].splitlines()), steps=True)
            require(data["log"].count("EXPERIMENT ") == len(PEER) and "\nstep " in data["log"], "no steps")
            seen += 1
            failed += slow
            for line in data["log"].splitlines():
                if line.startswith("slices "):
                    print(f"- {line[7:]}")
        except ERRORS as error:
            problems.append(f"{path.name}: {error}")
    if seen > 1:
        problems.append("more than one run")
    return problems, failed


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


def dialogs(directory, origin=None):
    """Openings of the rename dialog without a graph. The candidate passes only if none
    took over 50 ms. The comparison with M7 is for the operator."""
    receipts, problems = runs_of(directory)
    failed, openings, ids, seen = [], defaultdict(dict), set(), set()
    for path in receipts:
        try:
            meta, files = load_meta(path, origin, ids)
            lane, variant, n = meta["set"], meta["variant"], meta["round"]
            require(lane in DIALOGS and variant in VARIANTS and 1 <= n <= DIALOGS[lane][0]
                    and path.stem == f"{lane}-{variant}-r{n}-{meta['run']}", "invalid run identity")
            require(meta["attempts"] == DIALOGS[lane][1], "another number of openings")
            log = files["log"].splitlines()
            require("DONE" in log and not any(s.startswith(("FAIL", "TIMEOUT")) for s in log), "failed log")
            digest = hashlib.sha256()
            data = list(rows(files["csv"], meta, digest))
            require(digest.digest() not in seen, "replayed CSV with changed run or round")
            seen.add(digest.digest())
            require(len(data) == meta["attempts"] + 3, "missing openings")
            require(all(r[4:7] == ["rename-dialog", "off", "rename"] and r[7] == str(i)
                        for i, r in enumerate(data, 1)), "unexpected case")
            require(n not in openings[lane, variant], "duplicate round")
            openings[lane, variant][n] = [number(r[13]) for r in data[3:]]
        except ERRORS as error:
            problems.append(f"{path.name}: {error}")
    table(("Lane", "Build", "Processes", "Openings", "Median", "p95", "Longest", "Over 40 ms", "Over 50 ms", "By process"))
    notes = []
    for lane in DIALOGS:
        over = {}
        for variant in VARIANTS:
            byround = openings[lane, variant]
            missing = [n for n in range(1, DIALOGS[lane][0] + 1) if n not in byround]
            if missing:
                problems.append(f"{lane} {variant} missing rounds {missing}")
            values = sorted(v for part in byround.values() for v in part)
            if not values:
                continue
            over[variant] = [sum(v > limit for v in values) for limit in (40, WAIT)] + [len(values)]
            each = " ".join(str(sum(v > WAIT for v in byround[n])) for n in sorted(byround))
            print(f"| {lane} | {variant} | {len(byround)} | {len(values)} | {values[len(values) // 2]:.1f} | "
                  f"{p95(values):.1f} | {values[-1]:.1f} | {over[variant][0]} | {over[variant][1]} | {each} |")
            if variant == "candidate" and over[variant][1]:
                failed.append(f"{lane}: {over[variant][1]} of {len(values)} openings over {WAIT} ms, longest {values[-1]:.1f}")
        if len(over) == 2:
            a, b = over["m7"], over["candidate"]
            notes.append(f"{lane}, over {WAIT} ms: candidate minus M7 {100 * (b[1] / b[2] - a[1] / a[2]):+.2f} points, "
                         f"upper 95% bound {100 * upper_extra_rate(a[1], a[2], b[1], b[2]):+.2f}, "
                         f"chance of this or more if alike {chance(a[1], a[2], b[1], b[2]):.3f}")
    print("\n" + "\n".join(notes))
    return problems, failed


def memory(directory, origin=None):
    """What large replies really take. Judged is the graph's part: the same editor reply
    with and without two stored graph replies must differ by at most the budget. Both
    replies must be there when the most memory was used, and the editor's reply must have
    ended alike."""
    receipts, problems = runs_of(directory)
    failed, found, ended, ids = [], {}, {}, set()
    table(("Case", "Private before", "Peak, sampled", "Peak, system", "Growth", "Estimate of the reply", "Growth / estimate",
           "Text", "Graph text stored / at the peak", "Large replies at once", "Working set peak", "After",
           "Samples, longest gap", "Outcome"))
    for path in receipts:
        try:
            meta, files = load_meta(path, origin, ids, ("log",))
            lines = files["log"].splitlines()
            require("DONE" in lines and not any(s.startswith(("FAIL", "TIMEOUT")) for s in lines), "failed run")
            fields, outcome = {}, ""
            for line in lines:
                if line.startswith(("memory ", "load ", "process ")):
                    fields.update(p.split("=", 1) for p in line.split()[1:])
                elif line.startswith("outcome "):
                    outcome = line[8:]
            case = fields.pop("case")
            require(case == meta["set"] and meta["variant"] == "candidate" and case not in found, "another or a second case")
            require(fields.pop("sampler") == "outside", "sampled from within the measured process")
            gap = number(fields.pop("gap_ms"))
            v = {k: number(x) / 1048576 for k, x in fields.items()}
            require(int(fields["samples"]) > 10, "too few samples")
            peak = max(v["peak"], v["private_peak"])
            growth, estimate = peak - v["before"], v["inbox_cost"]
            found[case] = growth, v["after"] - v["before"]
            ended[case] = outcome, fields["bytes"], fields["rejected"]
        except ERRORS as error:
            problems.append(f"{path.name}: {error}")
            continue
        ratio = f"{growth / estimate:.2f}" if estimate > 1 else "refused before parsing"
        print(f"| {case} | {v['before']:.1f} | {v['peak']:.1f} | {v['private_peak']:.1f} | {growth:.1f} | {estimate:.1f} | "
              f"{ratio} | {v['inbox_text']:.1f} | {v['stored']:.1f} / {v['stored_at_peak']:.1f} | {fields['large_most']} | "
              f"{v['working_set_peak']:.1f} | {v['after']:.1f} | {fields['samples']}, {gap:.1f} ms | {outcome} |")
        if gap > 20:
            failed.append(f"{case}: {gap:.1f} ms without a sample, more than 20")
        if v["stored_peak"] > GRAPH_BUDGET:
            failed.append(f"{case}: stored graph text exceeds the {GRAPH_BUDGET} MiB of the smallest budget")
        least, held = 16 if case.endswith("-graph") else 0, (v["stored"], v["stored_at_peak"])
        if min(held) < least or max(held) > 0 == least:
            problems.append(f"{case}: {held[0]:.1f} MiB of graph replies stored and {held[1]:.1f} at the peak, not {least}")
    missing = {*MEMORY, *(f"{case}-graph" for case in MEMORY), *MEMORY_ALONE} - set(found)
    if missing:
        problems.append("missing cases " + ", ".join(sorted(missing)))
    print(f"\nAll values in MiB. The limit for the estimate of one message is {MESSAGE_LIMIT}, an emergency bound only.\n")
    table(("Editor reply", "Added by the graph at the peak", "Left by the graph", f"Budget {GRAPH_BUDGET} MiB"))
    for case in MEMORY:
        if case in found and f"{case}-graph" in found:
            if ended[case] != ended[f"{case}-graph"]:
                problems.append(f"{case}: the editor's reply ended differently with the graph, {ended[case + '-graph']} and not {ended[case]}")
            extra = [b - a for a, b in zip(found[case], found[f"{case}-graph"])]
            good = max(extra) <= GRAPH_BUDGET
            print(f"| {case} | {extra[0]:.1f} | {extra[1]:.1f} | {'kept' if good else 'exceeded'} |")
            if not good:
                failed.append(f"{case}: the graph takes {extra[0]:.1f} MiB at the peak and leaves {extra[1]:.1f}, more than {GRAPH_BUDGET}")
    return problems, failed


def files_run(directory, name, origin, same):
    """One run of measure-files.ps1: complete, unchanged, and of this campaign."""
    receipt = json.loads((directory / f"{name}.manifest.json").read_text(encoding="utf-8-sig"))
    require(receipt["run"] == name and receipt["status"] == "complete", "not complete")
    require(receipt["changed"] is False, "built from files that are not in the commit")
    for key, ext in (("result", "json"), ("writer", "writer.log"), ("log", "log")):
        require(digest_of(directory / f"{name}.{ext}") == receipt[key].lower(), f"{ext} digest mismatch")
    lines = (directory / f"{name}.log").read_text(encoding="utf-8-sig", errors="replace").splitlines()
    require(not any(line.startswith(("FAIL", "TIMEOUT")) for line in lines), "failed log")
    kind, scenario, condition, n = re.fullmatch("(cpp|py)-([a-z]+)-(.+)-r([1-9])", name).groups()
    require(receipt["program"] == receipt["m7" if condition.startswith("m7") else "candidate"], "made by another program")
    if origin:
        text = origin["text"]
        require(receipt["manifest"].lower() == origin["digest"], "made under another manifest")
        require(receipt["commit"] == text["commit"] and receipt["m7Commit"] == text["m7_commit"], "of another commit")
        for key in ("m7", "candidate"):
            require(receipt[key].lower() == origin["benches"][f"files-{key}"], "not a program of the manifest")
        require(text["servers"]["clangd"]["version"] in receipt["servers"]["clangd"].split()
                and receipt["servers"]["node"].lstrip("v") == text["servers"]["node"]["version"].lstrip("v")
                and receipt["servers"]["pyright"] == text["servers"]["pyright"]["version"], "with other servers")
        require({name: value.lower() for name, value in receipt["serverHashes"].items()} ==
                {name: server["hash"].lower() for name, server in text["servers"].items()}, "with other server binaries")
    for key in ("commit", "m7Commit", "m7", "candidate", "runner", "servers", "windows", "processors"):
        require(same.setdefault(key, receipt[key]) == receipt[key], f"another {key} than the other runs")
    run = json.loads((directory / f"{name}.json").read_text(encoding="utf-8-sig"))
    require((run["kind"], run["scenario"], run["condition"], run["round"]) == (kind, scenario, condition, int(n)), "the result of another run")
    require(run["status"] == "complete" and run["failures"] == 0, "incomplete, or requests without an answer")
    values = {key: [number(v) for v in run[key]] for key in (*FILE_OPS, "ticks", "stalls")}
    least = FILE_PLAN["attempts"]
    require(all(len(values[op]) >= least for op in FILE_OPS), f"fewer than {least} attempts")
    require(same.setdefault(str(values), name) == name, "the same times as another run")
    require(bool(values["ticks"]) or condition.startswith("m7"), "no graph ticks")
    values["started"] = receipt["started"]
    if not condition.startswith("m7"):
        values["graph"] = graph_accounting(run["graph"], run["graphAccounting"])
    return values


def odd_rounds(parts, limit):
    """Rounds that differ from each other round by more than the row may be slower, at p95 or
    in the middle. The rule is fixed beforehand. It only points at them: all count."""
    return [i + 1 for i, part in enumerate(parts)
            if any(all(abs(figure(part) - figure(other)) > limit for k, other in enumerate(parts) if k != i)
                   for figure in (p95, statistics.median))]


def by_round(parts):
    return f"{p95([v for part in parts for v in part]):.1f} ({'/'.join(f'{p95(part):.1f}' for part in parts)})"


def graph_accounting(counts, accounting):
    require("timeout" in counts, "timeouts of the graph were not counted")
    submitted, sent, finished, unsent = (accounting[k] for k in ("submitted", "sent", "finished", "unsent"))
    require(all(type(n) is int and n >= 0 for n in (*counts.values(), submitted, sent, finished, unsent)), "invalid graph outcome count")
    require(submitted == sum(counts.values()) == sent + unsent and sent == finished
            and sum(counts.get(outcome, 0) for outcome in ("answered", "timeout", "empty", "capped")) <= sent
            and counts.get("held", 0) <= unsent, "graph submissions and outcomes do not balance")
    return counts, sent


def timed_out(row, counts):
    """A ruling for graph requests that were sent and had no answer in time. None is dropped."""
    lost, every = sum(outcomes["timeout"] for outcomes, _ in counts), sum(sent for _, sent in counts)
    return [f"{row}: {lost} of {every} graph requests had no answer within the product's limit of 5 s. Each is a gap in the graph, "
            "not a wait of the editor. A reply whose decoder gets no processor time looks like this."] if lost else []


def files(directory, origin=None):
    """What it costs when other programs change files. measure-files.ps1 checks the messages
    and the diagnostics in a step of its own. Here its times are judged again by the rules
    of the gate, so against every control that has the same work. All rounds of a row are
    judged together, none is left out."""
    problems, failed, rulings, same, numbers = [], [], [], {}, range(1, FILE_PLAN["rounds"] + 1)
    if origin is not None:
        log = origin.get("files_report")
    else:
        log = next(iter(sorted((directory.parent / "logs").glob("*-files-report.log"))), None)
    lines = log.read_text(encoding="utf-8-sig", errors="replace").splitlines() if log else []
    if "ACCEPTED" not in lines or any(line.startswith("REFUSED") for line in lines):
        problems.append("measure-files.ps1 did not accept the results")
    if directory.is_dir():
        problems += [f"{p.name}: a run was repeated" for p in directory.glob("failed-*")]
    print("p95 of all rounds, in brackets that of each round.\n")
    table(("Row", "Operation", "M7", "M7 told", "Watch off", "Candidate", "Increase to the lowest/limit", "To M7 told",
           "Rounds that differ clearly", "Result"))
    for kind in ("cpp", "py"):
        for scenario in FILES:
            row, runs = f"{kind} {scenario}", defaultdict(list)
            for n in numbers:
                for condition in CONDITIONS:
                    name = f"{kind}-{scenario}-{condition}-r{n}"
                    try:
                        runs[condition].append(files_run(directory, name, origin, same))
                    except ERRORS as error:
                        problems.append(f"{name}: {error}")
            if any(len(runs[c]) < len(numbers) for c in CONDITIONS):
                continue
            for n in numbers:
                order = sorted(CONDITIONS, key=lambda c: runs[c][n - 1]["started"])
                if order != FILE_PLAN["order"][n - 1]:
                    problems.append(f"{row} round {n}: the order was {', '.join(order)}, not that of the plan")
            for op in FILE_OPS:
                parts = {c: [run[op] for run in runs[c]] for c in CONDITIONS}
                times = {c: p95([v for part in parts[c] for v in part]) for c in CONDITIONS}
                # The contract compares with both controls, M7 and the candidate without the watch.
                # M7 whose servers are told is no excuse, only an explanation for the operator.
                low = min(times[c] for c in CONDITIONS[:3])
                limit = 2 if op == "typing" else max(20, .1 * (low - EDIT_DELAY if op == "diagnostics" else low))
                near = limit * NEAR / 20 if op == "typing" else NEAR
                increase, result = times["candidate"] - low, "pass"
                if increase > limit:
                    result = OVER
                    told = times["candidate"] - times[TOLD]
                    failed.append(f"{row} {op}: {increase:.1f} ms slower at p95, at most {limit:.1f}" + (
                        f". M7 whose servers are told of the changes is as slow: only {told:.1f} ms more than that one" if told <= limit else ""))
                elif limit - increase <= near:
                    result = f"within {near:g} ms of the limit"
                    rulings.append(f"files {row} {op}: {increase:.1f} ms slower where {limit:.1f} is allowed. {len(numbers)} processes of each "
                                   f"condition and {sum(map(len, parts['candidate']))} attempts do not decide a row within {near:g} ms of its limit.")
                odd = [f"{c} {', '.join(map(str, found))}" for c in CONDITIONS if (found := odd_rounds(parts[c], limit))]
                print(f"| {row} | {op} | {' | '.join(by_round(parts[c]) for c in CONDITIONS)} | {increase:.1f}/{limit:.1f} | "
                      f"{times['candidate'] - times[TOLD]:.1f} | {'; '.join(odd) or '-'} | {result} |")
            for condition in ("off", "candidate"):
                for key, most, what in (("ticks", 8, "a graph tick"), ("stalls", WAIT, "a wait")):
                    longest = max((v for run in runs[condition] for v in run[key]), default=0)
                    if longest > most:
                        failed.append(f"{row} {condition}: {what} of {longest:.1f} ms, at most {most}")
                rulings += timed_out(f"files {row} {condition}", [run["graph"] for run in runs[condition]])
    print("\nmeasure-files.ps1 also refuses a candidate that ends with over 2 threads or 16 handles more. That is its author's check "
          "for leaks, not a limit of the gate.")
    return problems, failed, rulings


FORM_LINE = re.compile(r"form seconds=([\d.]+) batches=(\d+) files=(\d+)(?: reports=(\d+))?")
FORM_GRAPH = re.compile(r"form graph submitted=(\d+) sent=(\d+) finished=(\d+) unsent=(\d+) measured_answers=(\d+)")


def form_run(directory, path, origin, ids, same):
    """One run of typing in the main form. Returns its place and the keys: warm-ups, first
    ones after a rest, others."""
    meta, data = load_meta(path, origin, ids)
    condition, n = meta["condition"], meta["round"]
    found = re.fullmatch("form-live-(cpp|py)-([a-z]+)", meta["set"])
    require(found and found[2] in FORM and condition in FORM_CONDITIONS and n in range(1, FILE_PLAN["form_rounds"] + 1)
            and path.stem == f"{meta['set']}-{condition}-r{n}-{meta['run']}", "invalid run identity")
    require(meta["variant"] == ("m7" if condition == "m7" else "candidate"), "made by the program of another condition")
    require(digest_of(directory / f"{path.stem}.writer.log") == meta["writer"].lower(), "writer.log digest mismatch")
    require(meta["attempts"] == FILE_PLAN["form_groups"], "another number of attempts")
    lines = data["log"].splitlines()
    keys = [line.split(",") for line in data["csv"].splitlines()]
    require("DONE" in lines and f"rows {len(keys)}" in lines and not any(s.startswith(("FAIL", "TIMEOUT")) for s in lines), "failed log")
    servers = [SERVERS.fullmatch(s) for s in lines if s.startswith("servers ")]
    require(len(servers) == 1 and servers[0] and servers[0].groups()[:2] == ("1", "1"), "not one server")
    if origin:
        require(servers[0][3].lower() == origin["paths"][meta["servername"]], "another server was started")
    written = [FORM_LINE.fullmatch(s) for s in lines if s.startswith("form seconds=")]
    require(len(written) == 1 and written[0], "no count of the changed files")
    seconds, batches, changed, reports = number(written[0][1]), int(written[0][2]), int(written[0][3]), int(written[0][4] or 0)
    require(changed > 5 * seconds and batches >= (2 if found[2] == "switch" else 1), "too little was written")
    require((reports > 0) == (condition == "candidate"), f"{reports} reports of changed files")
    writer = (directory / f"{path.stem}.writer.log").read_text(encoding="utf-8-sig").splitlines()
    require(writer and re.fullmatch(rf"\d+ start {found[2]} seed {1000 + n}", writer[0])
            and re.fullmatch(rf"\d+ stop files {changed}", writer[-1]), "writer log does not match the run")
    outcomes = [line.split()[2:] for line in lines if line.startswith("graph outcomes ")]
    require(len(outcomes) == int(condition != "m7"), "unexpected graph outcome summaries")
    graph = dict((name, int(count)) for name, count in (part.split("=") for part in outcomes[0])) if outcomes else {}
    require(not outcomes or (len(graph) == len(outcomes[0]) and all(n >= 0 for n in graph.values())), "invalid graph outcome count")
    require((graph.get("answered", 0) > 0) == (condition == "candidate") and (condition == "m7" or "timeout" in graph), "unexpected graph activity")
    accounted = [FORM_GRAPH.fullmatch(line) for line in lines if line.startswith("form graph ")]
    require(len(accounted) == int(condition != "m7") and all(accounted), "no graph accounting")
    if accounted:
        submitted, sent, finished, unsent, measured_answers = map(int, accounted[0].groups())
        require((measured_answers > 0) == (condition == "candidate") and measured_answers <= graph.get("answered", 0),
                "unexpected graph answers during measured typing")
        graph = graph_accounting(graph, dict(submitted=submitted, sent=sent, finished=finished, unsent=unsent))
    expected = [[meta["run"], found[1], found[2], condition, str(n), str(g), str(k)]
                for g in range(1, FILE_PLAN["form_groups"] + FORM_WARMUPS + 1) for k in range(1, 6)]
    require([row[:7] for row in keys] == expected and all(len(row) == 12 and int(row[9]) > 0 for row in keys), "missing or unexpected keys")
    measured = keys[FORM_WARMUPS * 5:]
    for column, total, active, what in ((10, changed, True, "file writes"), (11, reports, condition == "candidate", "watcher reports")):
        counts = [int(row[column]) for row in measured]
        require(counts == sorted(counts) and 0 <= counts[0] <= counts[-1] <= total
                and (counts[-1] > counts[0]) == active, f"did not observe {what} during measured typing as planned")
    parts = ([], [], [])
    for row in keys:
        took, wait = number(row[7]), number(row[8])
        parts[0 if int(row[5]) <= FORM_WARMUPS else 1 if row[6] == "1" else 2].append((took, max(took, wait)))
    require(same.setdefault(str(parts), path.stem) == path.stem, "the same times as another run")
    return (found[1], found[2], condition, n), parts, graph, meta["begun"]


def form(directory, origin=None):
    """Typing in the real main form while another program changes files. The clock of a key
    begins when it is due and ends when it is drawn. The candidate must be as quick as M7 and
    as itself without watch and graph."""
    problems, failed, rulings, runs, ids, same = [], [], [], {}, set(), {}
    receipts = sorted(directory.glob("*.json")) if directory.is_dir() else []
    stems = {p.stem for p in receipts}
    if directory.is_dir():
        problems += [f"orphan evidence {p.name}" for p in sorted(directory.iterdir())
                     if p.suffix in (".csv", ".log") and p.name.removesuffix(".writer.log").removesuffix(p.suffix) not in stems]
    for path in receipts:
        try:
            place, *rest = form_run(directory, path, origin, ids, same)
            require(place not in runs, "a second run of the same round")
            runs[place] = rest
        except ERRORS as error:
            problems.append(f"{path.name}: {error}")
    numbers = range(1, FILE_PLAN["form_rounds"] + 1)
    print("p95 of all rounds, in brackets that of each round.\n")
    table(("Row", "Key", "M7", "Watch and graph off", "Candidate", "Increase/limit", "Longest wait M7/off/candidate",
           "Rounds that differ clearly", "Result"))
    for kind in ("cpp", "py"):
        for scenario in FORM:
            row = f"{kind} {scenario}"
            missing = [f"{c} round {n}" for c in FORM_CONDITIONS for n in numbers if (kind, scenario, c, n) not in runs]
            if missing:
                problems.append(f"{row}: missing {', '.join(missing)}")
                continue
            for n in numbers:
                order = sorted(FORM_CONDITIONS, key=lambda c: runs[kind, scenario, c, n][2])
                if order != FILE_PLAN["form_order"][n - 1]:
                    problems.append(f"{row} round {n}: the order was {', '.join(order)}, not that of the plan")
            for n in numbers:
                cold = [sum(max(t, w) > WAIT for t, w in runs[kind, scenario, c, n][0][0]) for c in FORM_CONDITIONS]
                if cold[2] > max(cold[:2]):
                    failed.append(f"{row} round {n}: {cold[2] - max(cold[:2])} wait(s) over {WAIT} ms in warm-ups that no control had")
            for which, name in ((1, "first after a rest"), (2, "next")):
                keys = {c: [runs[kind, scenario, c, n][0][which] for n in numbers] for c in FORM_CONDITIONS}
                parts = {c: [[took for took, _ in part] for part in keys[c]] for c in FORM_CONDITIONS}
                times = [p95([v for part in parts[c] for v in part]) for c in FORM_CONDITIONS]
                waits = [max(w for part in keys[c] for _, w in part) for c in FORM_CONDITIONS]
                increase, result = times[2] - min(times[:2]), "pass"
                if increase > 2:
                    result = OVER
                    failed.append(f"{row} {name} key: {increase:.1f} ms slower at p95, at most 2")
                elif 2 - increase <= NEAR / 10:
                    result = f"within {NEAR / 10:g} ms of the limit"
                    rulings.append(f"form {row} {name} key: {increase:.2f} ms slower where 2 are allowed, in {len(numbers)} processes of each condition.")
                for wait, what in ((waits[1], "without watch and graph"), (waits[2], "of the candidate")):
                    if wait > WAIT:
                        failed.append(f"{row} {name} key: a wait of {wait:.1f} ms {what}, at most {WAIT}")
                        result = "stall"
                odd = [f"{c} {', '.join(map(str, found))}" for c in FORM_CONDITIONS if (found := odd_rounds(parts[c], 2))]
                print(f"| {row} | {name} | {' | '.join(by_round(parts[c]) for c in FORM_CONDITIONS)} | {increase:.1f}/2 | "
                      f"{'/'.join(f'{w:.1f}' for w in waits)} | {'; '.join(odd) or '-'} | {result} |")
            rulings += timed_out(f"form {row}", [runs[kind, scenario, "candidate", n][1] for n in numbers])
    return problems, failed, rulings


def part_report(part, directory):
    origin = None
    problems = []
    if (directory.parent / "manifest.json").exists():
        if part is files:
            origin, _, _, problems, _, _ = read_origin(directory.parent, None)
        else:
            origin = read_manifest(directory.parent)
    weak, failed, *rulings = part(directory, origin)
    problems += weak
    for text in problems + failed:
        print(f"FAIL {text}")
    for text in rulings[0] if rulings else []:
        print(f"RULING NEEDED {text}")
    return int(bool(problems or failed))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--attempt", type=int, metavar="STEP", help="only say of which kind the attempt is that no record names yet")
    parser.add_argument("--with-files", type=Path, metavar="FOLDER", help="the campaign for changed files: judges both")
    parser.add_argument("--plan", type=Path, help="default: plan.json in the folder")
    parser.add_argument("--dialog", action="store_true", help="only openings of the rename dialog, folder dialog")
    parser.add_argument("--memory", action="store_true", help="only memory of large replies, folder memory")
    parser.add_argument("--files", action="store_true", help="only files changed by other programs, folder files")
    parser.add_argument("--form", action="store_true", help="only typing while files change, folder form")
    parser.add_argument("--ticks", action="store_true", help="only graph ticks step by step, folder steps")
    args = parser.parse_args()
    if args.attempt:
        print(attempt(args.directory, args.attempt))
        raise SystemExit(0)
    if args.with_files:
        raise SystemExit(overall(args.directory, args.with_files))
    only = dialogs if args.dialog else memory if args.memory else files if args.files else form if args.form else ticks if args.ticks else None
    raise SystemExit(part_report(only, args.directory) if only else report(args.directory, args.plan))
